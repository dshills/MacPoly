# Human Anatomy & Body Dynamics

**M1–M8 published · M9–M10 research prototypes · M11–M12 planned**

[Implementation plan and scheduling](HUMAN_ANATOMY_AND_BODY_DYNAMICS_PLAN.md)

An artist selects an adult character, enables **Body Dynamics → Breasts**, and plays a walk, a turn and a stop. The chest follows the skeleton. The softer surface lags briefly, changes shape with posture and settles. The artist compares the same movement with a fitted top, changes support, then saves the editable character or exports the performance.

Build **dynamic bones first**. Breast physics is the first application and the first visual acceptance test. Shape, motion and garment support are separate choices. The goal is believable motion across builds and activities, including moments when almost nothing moves. These are animation controls. Presets and test tolerances make no clinical or biomechanical claims.

## Scope and existing behavior

| Delivery | Included |
| --- | --- |
| First engine milestone | An opt-in, reusable dynamic control on a rig, deterministic clip evaluation, contact limits, editable bake |
| First artist release | Paired breast regions, limited rest shaping for detailed generated adults, a manual binding path for compatible imported rigs, fitted tops, Studio and scene controls, native persistence and baked GLB |
| M6–M12 | More anatomy controls, abdomen, gluteal, arm and thigh profiles, layered garment pressure, local volume cages and higher quality contact |

At published baseline `884299e4b`, [pose corrections](../docs/BODY_ANATOMY.md) address elbow and knee bends. [Hair motion](../Sources/PolyEvaluation/HairMotion.swift) shows how to sample a rig, respect hand keys and close loops. It samples in armature space and handles layered clips through their sources. Whole-object [cloth and soft bodies](../docs/CLOTH.md) solve a different problem. [Mesh motion](../Sources/PolyEvaluation/MeshMotionPlayback.swift) enters before skinning. Keep these paths intact.

Character Studio candidate `3c2105b8a` adds editable torso contours, chest depth, fitting, motion review and recipe previews. Those controls describe the resting torso. Extend the integrated version with local tissue shape and motion. The candidate is a design reference, separate from the published baseline above.

## Artist workflow

1. **Set the rest shape.** In Studio, adjust the rib cage with the existing chest controls. Optionally shape the paired breast regions. In the scene, use an existing mesh and select the chest joint and two influence areas. Show the character's own left and right.
2. **Check the attachment.** Overlay roots, painted weights, contact shapes and permitted travel. Mirror across the character's midline, then unlink to refine either side. Preview a still pose before playing a clip.
3. **Tune movement.** Begin with Natural. Compare Off and On at the same time, camera and pose. Play a stop or landing and inspect peak displacement and settling. Change support independently of the underlying body.
4. **Review clothing.** Inspect the same frames in a fitted top. Jump to a flagged crossing. Refit or correct the weights and rerun the check.
5. **Deliver.** Save settings, insert the character into a scene or bake a separate editable clip. Keep the source animation. Report exactly which motion survives GLB export.

## Requirements

### Dynamic bones

- **DB-01 · Binding.** Give each control a persistent ID, owning skeleton, driven joint, source attachment, rest frame, local axes, motion parameters, limits and collider references. Accept generated helpers or an explicitly selected free deform joint on a custom rig. Validate hierarchy, bind transforms and channel ownership. Reject cycles, missing joints, conflicting controls and unsupported transforms with an actionable reason. Do not infer anatomy from names or gender.
- **DB-02 · Input.** Evaluate the composed action, layer timing, parent motion, constraints and IK at the requested scene time. Sample the moving attachment in world space, including motion of the whole armature. Exclude this solve's own output. A change in camera, display rate or sampling order must never drive motion.
- **DB-03 · Response.** Drive a damped offset relative to the moving rest target. Account for inertia, stiffness, damping, world gravity, directional travel, angular limits and contact. Calibrate against the authored upright rest posture so enabling the feature does not apply gravity twice. A leaned or reclined static pose must find its own equilibrium. A stationary pose must not oscillate indefinitely.
- **DB-04 · Output.** Convert the response to parent-local channels of the driven controls. Preserve connected heads and locked channels. Use disconnected, parented helpers for translation. Apply offsets once before final corrective evaluation and skinning. Keep normal deformation, modifiers, hair and skirt playback available. An empty binding or a disabled region contributes zero offset.
- **DB-05 · Time.** Use physical seconds and a fixed simulation step. Support fractional ticks, reverse and random seeks, looping travel, changes of clip, cuts and teleports. Reconstruct from a defined initial state or a matching checkpoint. Reset at discontinuities. Close loops in the traveling character frame. Warn if a loop cannot settle within the solve budget.
- **DB-06 · Ownership.** Preview is transient. Bake creates an independent clip with ordinary local keys and the source performance. Disable the corresponding live response on that result. Protect all hand keys, pose overrides, existing swing tracks and unrelated actions. Editing generated keys takes ownership. Repeating a bake from unchanged input must not multiply offsets or silently replace edits.

### Breast shape and motion

- **BR-01 · Shape.** Offer projection, spacing, vertical placement and fullness on medium and high detail generated adults. Use bounded, smoothly blended rest offsets. Keep the sternum, back, neck, joint centers, topology, vertex identities and existing facial shapes intact. Default offsets are zero. Changing shape must not silently alter motion settings. Keep imported surfaces as authored.
- **BR-02 · Attachment.** Use one independent response per side, with a broad fixed root against the rib cage, a gradual falloff and a mobile outer region. Blend only the intended portion of chest weights into helper influences. Preserve normalized weights, the influence budget, protected joints and shoulder movement. Preview any redistribution. If the budget is exhausted, flag affected vertices and offer repainting. Removing setup restores the original binding or reports conflicting later edits.
- **BR-03 · Local deformation.** Combine limited translation and rotation with local corrective shapes where needed to keep the attachment smooth and approximate fullness during compression. Check for sliding roots, rigid swinging, flattening, folds and inverted triangles. The first release makes no guarantee of exact volume conservation.
- **BR-03a · M5 compression.** In the attachment frame, apply a smooth increase in resistance after 70% of each axis's allowed displacement. Solve the nonlinear restoring force at the time-step midpoint. Use the same equilibrium at startup and cuts. A sustained load must settle even at damping ratio 0.1. Generated Studio depth travel is the minimum of authored Z travel, 0.008 times height, and 0.024 times the smaller patch radius plus 0.07 times the projection depth. All lengths use meters. Store authored values in recipes and effective limits on generated rigs. Retain ordinary keys on existing projects until a deliberate re-bake.
- **BR-04 · Independence.** Link parameters by default and mirror axes correctly. Simulate each side separately, including when linked. A turn or contact with one arm can produce different responses. Editing an unlinked side leaves the other side's authored values unchanged. Relinking requires an explicit choice of source side.
- **BR-05 · Contact.** Use a chest-relative backstop and moving upper arm and forearm proxies. Limit travel toward the midline. Resolve contact within the allowed envelope and remove inward velocity. If constraints conflict, fall back to the closest safe authored pose and identify the side, collider and first failed frame. Report unresolved mesh crossings separately from proxy contact.

### Controls and garments

| Control | Meaning |
| --- | --- |
| Enabled, region, linked sides, reset | Switch effect, select influence area and reset only the selected scope |
| Response frequency in Hz, damping ratio | Control how quickly the tissue returns and how rapidly oscillation decays |
| Inertia, gravity response | Scale response to acceleration and to changes of orientation independently |
| Travel in mm on each axis, rotation in degrees | Bound translation and tilt relative to the attachment |
| Paint, mirror, protect | Edit attachment and mobile weights with the existing [weight tools](../docs/CHARACTER_POSING.md) |
| Support, 0 to 1 | Reduce available travel and increase restraint for the selected garment |

- **UI-01 · Editing.** Expose Body Dynamics in the scene rig inspector and the paired profile in Character Studio. Include units, finite ranges, keyboard entry, accessible labels, undoable resets, overlays and an Off/On comparison. One gesture is one undo step. Escape cancels it. Preserve a custom setting when switching preview modes.
- **UI-02 · Calibration.** Store a versioned Natural preset with explicit numbers and units. Tune from reviewed movement studies. Expose its values and allow per-side overrides. Avoid several sliders controlling the same underlying spring rate.
- **FIT-01 · Garment response.** Transfer the relevant influence to fitted shirts and blouses, including trim. Refit a changed rest shape. Apply support per covered region, with the strongest active support winning when layers overlap. Zero leaves the free response unchanged. Full support holds the authored fitted pose relative to the chest. Removing the garment restores the previous free response.
- **FIT-02 · Review.** Recheck affected motion fits after changing anatomy, weights, support or source motion. Preserve artist-authored edits and mark incompatible corrections stale. Distinguish sampled review from every-frame review. Check the complete underlying body, including hidden skin. Loose garments, arbitrary imported outfits and two-way cloth pressure need separate validation. Show that limit when applicable.

### Persistence, playback and delivery

- **IO-01 · Compatibility.** Old projects and Studio recipes load with dynamics absent. Untouched documents acquire no helpers, tracks, feature flags or new minimum reader. Disabling an existing setup preserves its editable data and returns the original deformation at the current rest shape. Save stable bindings, settings, preset version, overrides and bake provenance. Keep temporary simulation state out of both file formats. Version new data explicitly and fail clearly on unsupported required features.
- **IO-02 · Consistency.** Studio preview, Add to Scene, scene viewport, offline render and bake share one evaluation contract. Undo, redo, duplicate, save, reopen and remap preserve ownership and behavior. A missing target disables only its affected region and names the repair. Stale or cancelled jobs cannot publish into another revision or document.
- **IO-03 · Export.** Bake an evaluated copy for GLB with joint motion and any animated corrective weights. Include source layers and IK exactly once. Verify by reimporting and measuring the moving surface and garment. Report unsupported channels or influence loss before delivery. Keep editable dynamics in the native project and recipe. GLB carries sampled motion, without an expectation of runtime simulation.
- **IO-04 · Responsiveness.** Keep simulation independent of drawing. Bound cache memory and cancellation latency. Reuse solved samples across views only within the correct document, rig and revision. Recompute from the earliest affected sample, or from the start when dependencies are uncertain. Material color changes must not trigger a solve.

## Regional anatomy and whole-body requirements · M6–M12

M6 extends the existing paired chest implementation. M7 adds paired lower profiles. M8 extends the same controls to the torso and upper arms. M9 and M10 are research prototypes. M11 and M12 are planned work. Each stage must stay opt-in, preserve earlier saved projects and expose shared validated operations through native controls, MCP and supported scripting clients. Keep the same authored anatomy across preview, insertion, save, reopening and delivery. Record approximate and unsupported behavior. Use clothed adult characters and matched, repeatable motions for review.

### M6 · Anatomical regions and weight painting

- **REG-01 · Region space.** Define each region in its neutral attachment frame. Positive X runs outwards from its center and positive Y runs up. Left and right refer to the character. A normalized mask follows the same region through a build or detail change. Do not store transient vertex indices or change the rest shape. Start with the existing paired breast regions on detailed Studio figures.
- **REG-02 · Paint.** Display a front-facing influence map with a strength legend, protected boundary and visible editing side. Give artists a brush radius, a target influence, identical mirrored strokes or independent edits, and a way to restore and clear. Provide precise point input and show the result on the dressed preview. Keep masking independent of the link between spring settings. One stroke is one undoable edit. Escape cancels a draft. Reusing a mask on another compatible figure must not transfer rig IDs.
- **REG-03 · Protection.** Paint can attenuate or restore the generated influence. Zero pins the painted core to the original skinning. One restores the M5 envelope. Never recruit the protected rim, back, sternum or shoulder seams. Leave locked and unrelated influences alone. Retain the attachment share released by the mask, unit weight sums and the existing influence limit. Evaluate fitted tops and trim in the same region space as the body.
- **REG-04 · Storage.** Store a bounded ordered array of brush stamps in `breastDynamics.mask`. Reject incomplete, unknown, nonfinite or out-of-range values before publishing. A replacement array replaces the mask. An omitted mask preserves it and null clears it. Choose Studio v3 only with paint, v2 with unpainted dynamics and v1 without the setup. Turning response off retains paint. Keep static fits across motion edits and invalidate incompatible clip fits. Preserve the generated weights and editable helper keys in the native scene. GLB carries the skinned result and baked motion. Keep the Studio recipe for editable paint.
- **REG-05 · Evaluation.** At identical settings the original M5 result must be recovered by clearing the mask. Paint changes surface weights independently of the helper trajectory. No new deformation pass or persistent simulation cache is required. Reject over-budget edits as a unit. Provide an equivalent array operation in automation with the same validation, coordinates, ordering and results.

### M7 · Lower-body dynamics

Attach independently adjustable gluteal and upper-thigh profiles to the pelvis and femurs. Partition overlapping influences and protect hip creases, knees and the pelvis. Account for stride and asymmetric contact during sit, stand and landing. Transfer permitted movement to fitted lower garments without moving the waistband or feet. Start with bounded bones. Record contact and volume defects for M9.

- **LOW-01 · Attachment.** Append Glute.L/R on the pelvis and UpperThigh.L/R on the respective femurs after any chest controls. In neutral body space center the rear patches on the two seat lobes and the thigh patches 40% down the resized femurs. Use side-local outward X and upward Y. Reserve the central seam, front hip crease, belt, knee and lower leg. Each patch splits at most 80% of its own original donor share. Do not truncate other influences. Evaluate all controls against the same completed pose.
- **LOW-02 · Contact.** Fitted Studio panels share body vertices. Transfer the same field to fitted trouser meshes present at bind time. Preserve independent skirt motion. Retain 20% of the mobile fraction beneath a skirt and near a long shirt or jacket hem, fading to full transfer between 4.2% and 9.7% of body height below the hip for the latter. This conservative allowance does not model fabric pressure. For an optional seat plane, reserve space below each control and reuse the solver’s contact envelope. The plane cannot push an existing pose out of the seat.
- **LOW-03 · Controls.** Use independent enabled, left, optional right and optional mask values for glutes and thighs, plus global enable, fitted bottom support from 0 to 1 and optional seat height from 0.1 to 1.5 m. Travel on each axis respects the smaller of the authored value, 25% of vertical extent and 22% of patch radius. Preserve the authored values for reopening.
- **LOW-04 · Delivery.** In the absence of M8, require Studio recipe v4 exactly when `lowerBodyDynamics` is present. Otherwise apply REG-04. Reject unknown settings, invalid ranges and version mismatches before changing a draft. Store no new package fields. Preserve the existing helper-weight and key paths for native scenes and GLB. See [editing, patch semantics and replay](../docs/BODY_DYNAMICS.md#lower-body-motion).

### M8 · Torso and upper-body dynamics

Add optional abdominal, waist and upper-arm profiles. Preserve ribs, spine, elbows and shoulder attachments through twists and reaches. Compose posture and breathing with keyed poses before sampling soft motion. Do not add a second breathing cycle over a keyed one. Expose independent side controls and distinguish continuous breathing from inertial movement.

- **UP-01 · Binding.** Append paired Abdomen and Waist helpers to the spine and UpperArmSoft to the respective upper arms. Partition the original spine weights across front and flanks before applying masks. Center each arm field 51% toward the elbow with a radius of 27% of arm length. Protect fixed points and existing helpers. Transfer the same fields to fitted tops with room for sleeves.
- **UP-02 · Breathing.** Read the evaluated chest pitch relative to the pelvis on Idle. Account for posture style and authored cues. Follow the source timing without a second oscillator. Offer a fixed target and zero added expansion on any clip. Apply support, local travel limits and inertial response to the pose.
- **UP-03 · Contact.** Attenuate secondary movement near arm, forearm and torso capsules. Preserve source keys and leave a painted pin fixed relative to its original skin. Report residual garment overlap separately from baseline.
- **UP-04 · Delivery.** Require recipe v5 exactly when `upperBodyDynamics` is present. Otherwise apply LOW-04. Reject invalid and unknown settings atomically. Bake poses and contact into scene and GLB keys. Retain the existing package format. See [Upper body motion](../docs/BODY_DYNAMICS.md#upper-body-motion).

### M9 · Volume preservation

Compare a localized post-skinning cage with the bone-only result under leaning, bending and sustained seat contact. Preserve the boundary, prevent inversion and avoid compensating bulges outside the affected patch. Specify pose dependencies, bounded cache identity, cancellation, fallback and interchange before enabling another deformation stage. If the target cannot represent it, offer a measured bake or explicitly disclose the omitted correction.

#### Research contract

- **VOL-01 · Inputs.** Match the M5 chest, M7 seated lower body or M8 running upper body to its own motion-off reference after pose keys, IK, shape evaluation and skinning. Use world metres. Require matching topology, order and fixed rim. The target changes with the source pose. Do not compensate an intentional inhalation or undo an authored bend.
- **VOL-02 · Cage.** Form connected patches through mobile vertices. Require opposite directed edge pairs at each mobile vertex. Sum oriented triangle contributions relative to a shared origin. The common cap on the fixed boundary cancels in the difference. Use one signed displacement control per connected patch along the posed, area-weighted normals. Each point can travel at most the minimum of 3 mm, 6 mm times the original helper share and 70% of its existing displacement. Limit downward corrections at the support plane. Use up to 12 trials, keeping only an improvement with positive orientation relative to the reference and at least 25% projected triangle area relative to the input.
- **VOL-03 · Garments and safety.** Transfer through a fixed four-neighbour inverse squared distance stencil on the bind surface with a stabilizer of 10⁻⁷ m². Require an existing helper share, the closest sample within 80 mm and a correction bounded by garment influence. Check body and top orientation and fixed points before accepting each frame. Negative nearest-normal gaps at fitted vertices include concealed skin and trim. Separate already negative samples from new ones at −0.01 mm. Record remote sign changes beyond the sum of peak movements plus 0.01 mm separately. No sliding or two-way cloth solve is implied.
- **VOL-04 · Lifetime.** Keep one immutable patch layout and garment stencil per comparison. Discard all pose state between samples. No solved-frame cache. Cancel on entry, between patches, within the bounded search and before returning. Cancellation throws without changing the scene. Invalid topology or mismatched array lengths reject the study. Unsafe input orientation or displaced rim returns the original posed points and flags fallback. The checker rejects fallback frames and incomplete reports. Require a valid full report before treating output as a successful study.
- **VOL-05 · Future reuse.** Scope a reusable layout to the document, ordered body and garment geometry, triangulation, masks, weights, helper mapping, bind transforms and fit revision. Invalidate it after any change to those inputs. A solved result would also require the clip, exact sample time, completed pose, IK and morph state, support, collision planes, limits and solver revision. Color alone changes neither. Retain at most one layout per active study until memory and cancellation tests support more.
- **VOL-06 · Delivery.** Restrict the prototype to disposable CPU replays. Gate scene and GLB export because current keys omit the correction. Before any product exposure agree on cache ownership, fallback diagnostics and a measured deformation bake. Compare visible body and clothing within 1 mm at whole and half frames through the endpoint. Require the same reviewed operation, cancellation and history in Studio, MCP and scripting.

### M10 · Clothing interaction

Represent coverage, support and clearance per layer. Calibrate fitted, loose and overlapping garments separately. Compare with the unmasked posed body, distinguishing pre-existing crossings from new ones. Trial bounded two-way pressure against the one-way baseline with iteration limits and a stable fallback. Invalidate affected fits on recut, remove support on removal and preserve independent accessories.

#### Offline pressure trial

- **CLO-01 · Scope.** Use the unmasked Studio body and actual fitted top from M9 at matching source times. The one-way reference includes the M9 correction and its transfer to the garment. The opposing response begins from those exact points on every frame. Keep layers, forces and any failed attempt out of source recipes, scene data, exports and caches.
- **CLO-02 · Coverage.** Sample helper-weighted shirt or blouse points against the posed skin. Use the current surface index and its corner IDs for barycentric transfer because posing can split folded faces. Saturate coverage at a combined share of 0.125. Reserve the existing rest clearance up to 12 mm for shirts and 16 mm for blouses. Suppress pressure on stationary points and at existing gaps below −1 mm. Let a newly penetrated fixed edge constrain only the mobile triangle beneath it. Bound each skin shift by 1.5 mm, 6 mm times its helper share and 30% of its existing displacement.
- **CLO-03 · Layers.** Build disposable panel meshes from active fabric triangles excluding trim. Use a bind-space trunk cut, a front cut for Run and blouses, and exclude 34 mm on either side of the blouse button centreline. Keep panel membership stable during animation. Give lining, loose panel and overlap 1.4, 4 and 2.8 mm spacing respectively. Their response to the fitted top's normal travel uses follow factors 0.86, 0.40 and 0.62. Apply the overlap to one side. Compare adjacent samples and signed nearest-surface gaps before and after pressure. There is no general pattern import, friction, continuous collision detection or free cloth simulation.
- **CLO-04 · Solve.** At each sample process layers from inside out. Apply equal and opposite loads from positive clearance deficits scaled by coverage and strength. Use dimensionless compliance 0.45 for skin, 0.56 for shirt, 0.74 for blouse, 0.32 for lining, 0.85 for loose and 0.45 for overlap. Relax 34% toward each bounded target simultaneously. Limit fabric travel to 2.5 mm. Stop at a maximum update of 10⁻⁸ m or 32 passes. These are displacement controls without calibrated physical pressure units.
- **CLO-05 · Failure and release.** Rebuild from the original cut after edits and remove the top's offsets on removal or recut. Retain boots and gloves. Zero strength must be identical to the one-way reference. On iteration exhaustion or unsafe skin or primary fabric orientation restore the one-way frame and flag failure. Refuse invalid panel geometry, unsupported penetration, incomplete reports and export. Check cancellation during each solve and before publishing a frame. Keep earlier complete frames for diagnostics. Require E and the [pressure replay checks](../docs/BODY_DYNAMICS.md#m10-clothing-interaction) before accepting a combination.

### M11 · Integrated human performance

Combine finalized pose, IK, expression, gaze, lid motion, breathing, body regions, hair and clothing in a documented evaluation order. Preserve head and eye attachments, facial morph IDs and explicit key ownership. An authored face track owns the entire motion. Recheck automatic blinks separately on unkeyed Idle. Include the Studio eye adapter when available and report material or shading differences independently of motion.

### M12 · Production readiness

Freeze versioned response presets, migrations and delivery contracts. Bound memory and seek latency with multiple figures and layered garments. Require cancellation, rollback, repeatable previews, visual review, client parity, backward compatibility and measured interchange results. Document unsupported inputs, repair instructions and the verified hardware and release revisions.

## Release decision

The [plan](HUMAN_ANATOMY_AND_BODY_DYNAMICS_PLAN.md) defines measurements, fixtures and owners for these requirements. Require passing automated checks and a recorded side-by-side visual review. A numerically stable result can still look implausible. Reject conspicuous oscillation during quiet motion, synchronized movement during one-sided contact, visible clipping, detached roots and abrupt loop resets. Record any untested garment, rig or export path explicitly.

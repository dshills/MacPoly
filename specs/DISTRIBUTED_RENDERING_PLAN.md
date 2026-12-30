# Distributed rendering implementation plan

[Feature specification](DISTRIBUTED_RENDERING_SPEC.md) · [M1 and RTX results and remaining gates](../docs/DISTRIBUTED_PROOF.md)

The first demonstration is a short animation delivered from two M1 Macs while the M4 Pro remains available for editing. Unplug one worker mid-frame, resume it and show exactly which frames survived. The same captured task must be readable by a standalone C++ program before any networking work is accepted. The first RTX demonstration replays that task unchanged.

## Decisions to protect

- Extend [shot delivery](../Sources/MacPoly/DeliveryPanel.swift). The existing [headless delivery command](../Sources/MacPolyCLI/DeliveryCommand.swift) is a useful control run. Copying a project to each Mac would bypass the portable scene contract.
- Separate the ability to **free the editing GPU** from the claim that a pool **finishes sooner**. Measure both. Keep local delivery as the default.
- Prove the worker interface with Metal first. Design the independent C++ reader, renderer capability negotiation and film fixtures in the first milestone. Defer CUDA kernel work until the M1 proof.
- Use the tracked Xcode project. Keep SDKs and the C++ worker build separate. Before implementation, agree on the target graph, shared types and project membership. No new document fields should be needed.

## Sequence and exit criteria

### Phase 0 · Freeze inputs and prove portability · DR-02, DR-03, DR-07

1. Record integration SHA, shader hashes, machine inventory and local delivery behavior. Select redistributable fixtures and save exact settings, linear reference films, region masks and hashes. Use disposable generation directories under each checkout's `.build`.
2. Inspect [scene evaluation](../Sources/PolyEvaluation/RenderPacket.swift), [Metal packing](../Sources/PolyMetal/MetalPathTracer.swift), [the CPU tracer](../Sources/PolyMetal/CPUPathTracer.swift) and [film output](../Sources/PolyMetal/PathTraceTiles.swift). Trace one triangle from evaluated vertices to a primary hit, a texture sample and an output pixel. Document the exact equations, units, precision boundaries and sampler vectors for `surface-1`. Inventory unsupported features by entity.
3. Add versioned scene, film and worker schemas under `Schemas/`, valid and refused fixtures under `Fixtures/`, a Swift writer and reader, and an independent C++ reader and film writer built with CMake. Pin canonical JSON serialization, digest framing, size limits and error codes in cross-language tests. Keep this target free of Apple and NVIDIA frameworks.
4. Implement a CPU-only C++ diagnostic that decodes the exported scene, projects asymmetric geometry and returns a known film. Check round trips with Swift. Include a capability fixture representing an NVIDIA device, clearly marked simulated. No hardware claims follow from it.

**Exit** — Export twice in fresh processes with different in-memory IDs and get identical manifest and buffer digests. Swift and C++ agree on transforms, UV orientation, frame time, sampler vectors and film contents. Both refuse malformed lengths, invalid indices, nonfinite values, unknown required operations and unsupported versions. Build the reader on macOS for the M1 proof. Require a Linux build before phase 5 and record that platform as unverified until then.

### Phase 1 · Trace a saved task without the editor · DR-02, DR-03

1. Lower a full-quality evaluated source frame to the phase 0 contract. Resolve camera cuts, rational time and baked simulation before extraction. Add a preflight that reports unsupported features without replacing them.
2. Extract the shared Metal preparation path below scene evaluation. Adapt the portable scene to that path, preserving local output and shader behavior. Reuse the existing tile tracer for bounded memory. Keep any changed Metal source and embedded copy together.
3. Add a headless replay command that accepts only the task manifest and its blobs, writes the raw response to a private directory and emits timing and device metadata. On the Mac, import, validate and resolve the film. Compare against direct local delivery on the same device.

**Exit** — Remove access to the source package after export. The saved task still renders. Match the image gates below for opaque, textured and transparent cases. Reject omitted textures, unavailable bakes and unsupported shaders. Verify local delivery and prior resume fixtures still pass.

### Phase 2 · Send one frame to the M1 mini · DR-01, DR-04, DR-05

1. Implement an authenticated, opt-in worker and a transport-independent coordinator in PolyJobs. Use a fake clock and in-process transport for failure tests. Freeze a request and response example for every operation. Negotiate limits, pin identities, enforce grants and transfer only missing content.
2. Add worker lifecycle, budgets, heartbeat, cancellation and cache accounting. Detect disk exhaustion before accepting a blob. Do not expose a general command server. Separate worker installation and operation from the editor process.
3. Extract local finishing and receipt publication from [DeliveryRunner](../Sources/PolyJobs/DeliveryRunner.swift) behind a single serialized writer. Preserve the local renderer identity for old jobs. Give distributed generations a distinct versioned identity. Keep existing output collision, lock and immutable publication checks.
4. Use the M4 Pro to dispatch one still to the M1 mini, return the film and publish an EXR. Repeat with a new camera and identical mesh and texture blobs under a still-active cache grant. Compare with the mini's direct render.

**Exit** — No local source tracing. Show the mini's verified receipt and zero retransmitted bytes for unchanged resident blobs. Repeat after cache eviction and verify missing blobs are requested again. Exercise unpaired peer, revoked approval, incorrect digest, malformed film, stale result, disconnect and no space. No invalid output is accepted. This remains an engineering demonstration until phase 4.

### Phase 3 · Prove two-worker delivery and recovery · DR-01, DR-04, DR-05

1. Refactor the serial [delivery schedule](../Sources/PolyJobs/DeliveryPlan.swift) into bounded ready tasks. Retain dependency validation and ordered finalization. Reuse [simulation checks](../Sources/PolyJobs/SimulationDelivery.swift). Journal attempts and receipts separately. Use the same generation lock for local and distributed attempts.
2. Add per-device queues, capability and profile eligibility, dynamic assignment, backpressure and retry limits. Start with independent shots. Enable same-shot work only for a qualified M1 pair. Otherwise keep each shot pinned, record the failure and leave same-shot distribution open.
3. Add durable pause, resume, cancellation, restart epochs, idempotent submission and acknowledgement. Inject interruptions before and after image, receipt, movie, seal and publication boundaries. Test late arrival after reassignment, cancellation while receiving, changed source and conflicting output reservations.

**Exit** — Complete the M1 proof below. Compare every accepted frame to its same-device control. Demonstrate both M1s working concurrently, recovery of valid partials and a playable movie in frame order. Report throughput and bottlenecks even if a single machine wins.

### Phase 4 · Complete the artist and automation workflow · DR-01, DR-06

1. Connect the app queue, persistent coordinator host, worker controls, pairing review, preflight, progress and receipts. Preserve job lifetime when documents close. Show explicit authorization scope, clear rejection reasons and a route back to local delivery.
2. Wire the shared operations alongside [MCPDelivery](../Sources/PolyMCP/MCPDelivery.swift). Update tool schemas, handlers, [discovery and file classifications](../Sources/PolyMCP/MCPToolGuide.swift), grant checks and scripting policy. Prevent preview or confined clients from causing network side effects.
3. Refresh `Schemas/tools-v1.json` and the scripting schema if affected. Regenerate Python, TypeScript, Go, Rust, C and C++ with `Scripts/scripting/generate.py`. Extend language conformance tests. Document native, MCP and scripting examples together in the delivery guide.
4. Exercise every row of DR-06 locally through the native UI, actual MCP requests and a generated script client. Run the same frozen two-shot job in separate fresh destinations. Compare normalized task identities, decoded frames, status, receipts and rejection reasons. Repeat with a denied transfer, changed review, cancellation and a failing staged script. Verify the original document and undo history are unchanged.

**Exit** — All three surfaces pass the same operation and refusal matrix. Record any missing row as partial. The supported Metal release scope is limited to verified profiles. Do not advertise CUDA availability yet.

### Phase 5 · Add a Linux RTX worker · DR-03, DR-05, DR-07

The [implemented pilot](../docs/DISTRIBUTED_RENDERING.md) shares a Python TLS transport between the Metal and C++ workers. [Hardware evidence](../docs/DISTRIBUTED_PROOF.md) scopes support to the measured cases. At UHD size the coordinator requires four or more samples on revision 2 RTX workers and 64 or more on legacy RTX workers. The four- and 64-sample cases have separate hardware evidence.

1. Extend the C++ executable with the same authenticated protocol, limits and replay mode. Pin the compiler, CUDA toolkit, OptiX headers, driver and GPU model used for qualification. Build a capability probe and small startup render. An unsupported runtime must disable the adapter with a useful reason.
2. Implement mesh upload and instancing, OptiX traversal, camera generation, hit and miss programs, texture and light evaluation, shading, sampling and linear accumulation. First return diagnostic hit IDs, barycentrics and normals. Compare them with phase 0 before enabling beauty output. Track peak VRAM and release resources after cancellation.
3. Replay the M1 fixtures on an actual Linux RTX device. Compare with CPU and Metal controls under the gates below. Investigate errors by pixel, bounce and material. Then run the same LAN still, sequence, device loss, out-of-memory, resume, profile mismatch and three-surface tests. Simulate unavailable drivers separately.
4. Demonstrate Metal and RTX processing separate shots in one delivery using a reviewed per-shot assignment extension to DR-06. Preserve each shot's profile across retries. Until that extension passes parity, submit separate jobs per backend.

**Exit** — Publish a scoped compatibility matrix and evidence for the exact RTX hardware, driver, scene features and build tested. No automatic fallback to another backend. Keep Windows, additional material families and per-frame splitting separate.

### Phase 6 · Expand only from measured gaps · DR-08

Prioritize the most frequently refused artist scenes. Add one tested capability at a time, including its CPU reference, Metal and RTX evidence and refusal on older workers. Evaluate Windows independently. Only pursue tile or sample splitting after comparing communication cost with whole-frame rendering. Require equivalence for seams, crop coordinates, uneven sample ranges, duplicate results and restart. Cloud operation needs its own design review.

## M1 hardware proof

Use the same reviewed Release source and shader revision on all three Macs. Record chip, memory, OS, power mode, thermal state, load, network type and measured throughput. Coordinate exclusive GPU and UI checks on each machine. The concurrent pool run is one coordinated experiment.

| Machine | Distinct responsibility | Evidence |
| --- | --- | --- |
| M4 Pro | Freeze and evaluate, dispatch, finish and publish. Edit a separate document while the pool works. | Frozen source hash, zero coordinator source trace calls, queue log, editor latency, final generation and movie |
| M1 mini | Cold and warm cache, low memory limit, worker interruption, reconnect and stale attempt | Byte counts, peak memory, refusal, expiry, retry and cleanup |
| M1 Pro | Direct linear reference, sustained sequence, out-of-order return, takeover when eligible | Frame times, match metrics, accepted task IDs and load distribution |

**Fixtures.** Build a labeled asymmetric UV chart with a mirrored instance, a diffuse room with a moving object and colored point light, and a glossy or volumetric refusal case outside `surface-1`. Use a fixed camera, exposure, sampler and frame rate of 24 fps. Save the exact plan and assets. Include a transparent still, an opaque still, a static hold for detecting flicker and cuts that switch between two cameras. Use 640 × 360 at 64 samples and four bounces for comparison, plus one 3840 × 2160 still for memory and transfer. Keep analytic edge probes away from ambiguous triangle boundaries.

**Run order**

1. Render direct local controls and isolated replay on each device. Repeat the same static frame three times per device. Compare raw film and displayed output. Test a moving object and a separate static hold with identical sample indices.
2. Deliver two 24-frame shots, one per M1, without local tracing. Encode one movie per shot from ordered PNG frames and keep the raw reference films for comparison. Confirm both workers overlap in time and receive only their assigned inputs. Verify 48 unique frame receipts, two movie receipts and 24 decoded frames per movie.
3. For qualified devices, run one 48-frame shot with a shared ready queue. Force alternating devices for a diagnostic hold, then enable dynamic scheduling. Disconnect the mini during an active frame. Verify expiry, reassignment to the Pro and refusal of the mini's late result. If unqualified, demonstrate waiting for the original worker and test reassignment with matching test workers. Mark physical failover unverified.
4. Stop the coordinator after an image write and before its receipt. Resume and compare the final task set to an uninterrupted run. Check that durable work was reused and incomplete work recomputed. Test revoked trust, repeated submit, duplicate acknowledgement, cancellation in flight and a changed dependency. Never alter a sealed generation.
5. Time identical jobs on each M1 alone, the pool and the M4 Pro locally. Record one cold and three warm runs per configuration. Compare median end-to-end times from acceptance to seal, including preparation, transmission, finishing and retries. Report pool speedup as fastest single M1 time divided by pool time and compare separately with the editing Mac. Report interactive latency with and without background coordination. Claim acceleration only for measured cases.

## Acceptance and evidence

The following thresholds are proposed for the controlled fixtures. See the hardware report for runs recorded so far. Freeze masks, thresholds and seeds before running hardware comparisons. A failed gate blocks the affected capability. Keep failing examples for investigation.

| Check | Pass condition |
| --- | --- |
| Protocol and ownership | Exact fixture digests, channel types, dimensions, sample intervals and task set. Zero unauthorized asset bytes, duplicate commits, stale accepts, corrupt receipts or writes outside the reservation. |
| Same-device replay | Direct versus transported linear film with the same build and seed. Relative RGB RMS ≤ 0.01%, maximum absolute alpha error ≤ 0.00001 and exact diagnostic interior IDs. Report byte equality separately. |
| Cross-device qualification | At matched sampling, relative linear RGB RMS ≤ 0.5% per frame and ≤ 1% in every predeclared lit region. Absolute alpha error ≤ 0.001. No missing geometry, flipped maps or wrong camera. Compare NVIDIA separately against both references. |
| Motion and hold | Compare the difference between successive delivered frames to that of a single-device control. RMS of the residual ≤ 1/255 on display RGB scaled to 0–1 for each transition. Inspect worst pixels and play at 24 fps. Any visible alternating flash blocks shared-shot use. |
| Recovery | With one compatible spare, lost work becomes eligible within 35 seconds of last renewal under default settings. No result from an expired attempt commits. The recovered job has the same verified frame set and meets the same image gates. |

For the selected pixels, compute relative RGB RMS as `sqrt(sum((test - reference)^2) / sum(reference^2))` across RGB channels. For wholly black regions require absolute RGB RMS ≤ 0.0001. Compare unfiltered, unclipped scene-linear values and report peak error with pixel locations. Hash transfer bytes for integrity. Pixel metrics and playback decide visual compatibility. Preserve individual CPU and Metal results if they disagree.

Store the run manifest, settings, hashes, per-frame JSON receipts, retry timeline, raw film differences, playback clip and timing table under `.build/distributed-rendering/<revision>/<run>/`. Include failures, skipped devices and permission refusals. Use a short side-by-side review clip and one annotated worst frame for artist review.

## Integration checklist

- One writer per shared file. Coordinate changes to PolyCore, PolyEvaluation, PolyMetal, PolyJobs, app state, project membership and embedded shaders. Keep portable reader work and fixture creation independent after phase 0 interfaces are agreed.
- Run focused tests in PolyJobsTests, PolyMetalTests, PolyMCPTests, MacPolyIntegrationTests and MacPolyUITests as relevant. Add standalone C++ tests for the protocol and adapters. Run `Scripts/check.sh unit`, `recovery`, `metal`, `ui` and `docs` for affected areas. Use `exchange` if package handling changes.
- Run `python3 Scripts/scripting/generate.py --check` and `python3 Scripts/scripting/check.py <macpoly> <disposable-project.macpoly>` for client changes. Run the full application suite in the background on the integrated revision. Record each check against its actual SHA.
- Roll back by disabling remote dispatch, draining or cancelling leases and retaining local receipts. Older local jobs remain usable. Never reinterpret a partially distributed generation as an ordinary local resume. Start a new local generation if the selected profile cannot be restored.

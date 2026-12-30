# Distributed rendering for MacPoly

**Proposed design · DR v1** · [Implementation plan and acceptance runs](DISTRIBUTED_RENDERING_PLAN.md)

A Mac artist can send a single expensive picture or an animation to paired computers, keep editing, see which frames are safe on disk and recover after a machine leaves. The editing Mac owns the scene and the finished files. A worker needs only a renderer and the evaluated data for its assignment.

The first hardware proof uses an M4 Pro as coordinator and an M1 mini and M1 Pro as Metal workers. The Linux CUDA/OptiX adapter has [scoped RTX 5070 Ti evidence](../docs/DISTRIBUTED_PROOF.md). Other devices require independent qualification. The [pilot guide](../docs/DISTRIBUTED_RENDERING.md) describes implemented entry points. The remaining operations below are design targets.

## DR-01 · Artist workflow

1. In **Render → Shot delivery**, save a job and source as today. A shot with equal start and end is a still. Select **This Mac** (unchanged default), **One worker** or **Worker pool**. The latter two exclude local tracing by default. Allow selecting this Mac as an eligible device explicitly.
2. In **Render → Render Network**, pair workers and select the allowed machines. Show verified identity, availability, engine and build, usable memory, capabilities, cache use and last contact. Show why an ineligible worker was excluded. A worker owner can disable service, drain after a frame or set local memory, disk and idle-only limits. The coordinator cannot raise these limits.
3. **Check job** reports the frozen input revision, frame count, selected rendering profile, devices, missing features, estimated peak memory and cold and cached transfer bytes. Name the assets that must leave this Mac. Report an unknown estimate honestly. No scene data leaves during review.
4. **Queue Job** returns a stable job ID immediately after durable acceptance. Show progress by verified frames, current leases, worker, retries, transfer and rendering time, previews of committed frames and an ETA once measured rates exist. The artist can pause, resume or cancel. Closing a document leaves the job running. Quitting the coordinator checkpoints and stops dispatch. Recovery requires an explicit resume.
5. Open the sealed generation in the existing review slots. Editing the original document during rendering cannot change a submitted frame. To change the camera, engine or renderer profile, start a new generation.

The first release covers a private LAN, one coordinator per generation and autonomous whole-frame workers. A worker can tile internally. Interactive viewport streaming, live distributed simulation, shared scene editing, cloud billing and multi-coordinator failover are outside v1. Local rendering and manual [shot delivery](../docs/PARITY_DELIVERY.md) continue offline without discovery, pairing, CUDA or a new project format.

## DR-02 · Execution boundary

| Coordinator on the Mac | Worker on macOS, Linux or later Windows |
| --- | --- |
| Freeze and validate the job, package, dependencies and output reservation | Advertise a measured device budget and supported render features |
| Evaluate scene, clip, camera cuts, constraints, deformation, baked dynamics and exact frame time | Request only missing blobs, build local acceleration structures and trace the assigned frame |
| Lower evaluated data into a versioned scene description | Return raw linear film, render statistics and execution identity |
| Verify, composite, apply color and denoising as requested, encode movies and publish receipts | Release temporary allocations, retain only permitted cached assets |

Use the [delivery schedule](../Sources/PolyJobs/DeliveryPlan.swift) for shot and frame dependencies, including offsets. Only ready source frames leave the coordinator. Composite and movie tasks wait for verified inputs. Baked simulation data must match the timeline and cover the requested frames. Reject unresolved particles, missing inputs, unbaked state or unavailable shutter samples. Keep source documents, audio, scripts, file paths, edit history and unused assets local.

[RenderPacket](../Sources/PolyEvaluation/RenderPacket.swift) is the extraction boundary. Its process IDs, Swift memory layout and Metal resources have no wire meaning. The existing [frame backend](../Sources/PolyJobs/FrameRenderBackend.swift) can return a finished PNG and request project data. Dispatch below that finishing step, at the linear film boundary. A worker must be able to render a saved fixture with no access to the original project. Use the same lowering for local compatibility tests, both M1s and NVIDIA.

## DR-03 · Portable render contract

Version the network protocol, scene schema, film schema and shading semantics separately. Put a major and minor version and a required-feature list in each manifest. Require matching majors and support for every required feature. Ignore only explicitly optional metadata. Reject a newer rendering behavior until advertised. Never silently drop a map, material, pass or sampling option.

**Scene manifest.** Use bounded UTF-8 JSON metadata and immutable binary buffers identified by SHA-256 of their uncompressed bytes. Use RFC 8785 canonical JSON with cross-language golden bytes. Encode 64-bit ticks and counters as decimal strings to preserve precision. Send the exact manifest bytes that were hashed. Numeric buffers are tightly packed little-endian typed arrays, with explicit component count, element count, byte length and semantic. Specify floats by IEEE width and indices as unsigned 32-bit. No native struct padding, pointer, archive extraction or platform handle crosses the boundary. Validate sizes, products, ranges, finite values, references and indices before allocation or GPU upload.

| Group | Required semantics |
| --- | --- |
| Frame | Stable shot ID, absolute frame, rational rate, evaluated tick, full film size and integer half-open pixel window. Origin at top left. Include sample start and count, seed, sampler revision, bounces, clamp and integrator settings. |
| Space and camera | Follow [SCN-01](SPEC.md). Meters, right-handed, +Y up, camera −Z forward, column vectors, column-major matrices, counterclockwise fronts, parity-aware normals and tangents. Preserve Double world origin and camera transform, Float local geometry, lens, projection, clipping and pixel aspect. |
| Geometry | Stable mesh and instance IDs, indexed triangles, per-corner normals and top-left UVs, slot assignments and transforms. Share rigid meshes by digest. Separately address changing vertex streams. Preserve instance identity under reordering. |
| Appearance | Typed material operations and parameter units with versioned defaults, light type, energy and falloff, environment, texture digest, color interpretation, sampler and wrap. Never send shader source, native binaries or arbitrary project graphs for execution. |
| Time | Evaluate on the coordinator at the job rate. For future motion blur carry each shutter evaluation time, weight, and corresponding transforms or geometry. A single midpoint cannot substitute for the requested shutter. |
| Film | Requested planes, names, component types, working color space, alpha convention and background policy. Require a defined meaning and miss value for each additional pass. |

**First common profile, `surface-1`.** Perspective pinhole camera, triangle meshes and rigid instances, opaque diffuse surfaces with a constant or one linearized base-color texture, point lights, constant environment, fixed sampling, full-frame path tracing and linear RGBA beauty. Include explicit transparent-background support in the fixture suite. No adaptive sampling, blur, volumes, hair, displacement at render time, procedural closures, extra passes or denoising in this profile. Evaluated geometry may already contain deformations. Reserve separate feature IDs for extensions. Match the local path tracer's exact shading and sampling rules in a written table and executable vectors before freezing version 1. Reject unsupported requests with affected entity IDs and a local alternative.

**Worked assignment.** For shot `Turn` at frame 12 of a 24 fps plan, the coordinator evaluates at 0.5 seconds. The 640 × 360 source task requests window `[0,640) × [0,360)`, samples `[0,64)` and four bounces. The mini already has the mesh and texture, so only the new scene manifest and changed transforms need uploading. The expected uncompressed result is 3,686,400 bytes. If the mini disappears and the Pro qualifies for the same profile, the Pro receives the same task and sample interval under a new attempt. A late mini result cannot replace the Pro's frame.

**Film response.** Require top-to-bottom, scene-linear, premultiplied Float32 RGBA with explicit primaries and transfer, one sample count per frame for this profile. Reject nonfinite colors, out-of-range coverage, wrong bounds, extra or absent channels, incorrect sample coverage and inconsistent byte counts. Preserve highlights above one. The Mac maps planes to [FilmTile](../Sources/PolyMetal/LinearFilm.swift), writes linear EXR or resolves the display output once. Future IDs stay integer and depth keeps its declared convention. No averaging of IDs, display PNGs or already denoised images.

The cost is significant. A 3840 × 2160 Float32 RGBA frame is 132,710,400 bytes, about 1.06 seconds on an ideal 1 Gbit/s link before overhead. Show return traffic in the estimate. Stream bounded chunks and allow negotiated lossless compression. Measure cold upload, repeated upload, GPU work, readback, return and finishing separately. A fast preview may be cheaper locally.

## DR-04 · Network, permissions and data lifetime

- Service and discovery are off by default. An enabled worker advertises via DNS-SD on the chosen LAN interface or accepts manual pairing by address. Use HTTPS with TLS 1.3, locally confirmed certificate fingerprints on both ends and pinned mutual authentication after pairing. Discovery names confer no trust. A changed identity requires fresh approval.
- The coordinator initiates connections. Workers expose only typed render operations. Require local confirmation to trust a peer, authorize project transfer to named peers or expand that set. Bind a grant to the frozen source, device identities, output scope and requesting client. Pairing by itself never authorizes export. Revocation stops new transfers, invalidates leases and requests cleanup. Explain that a recipient may retain bytes already sent.
- Each request carries protocol version, request ID and operation. Job traffic also carries job ID, coordinator epoch, task key and attempt ID. Negotiate capabilities and byte limits before offering work. Exchange manifest and missing-digest list, upload verified chunks, start the lease, poll progress and renew, stream result, acknowledge durable receipt or discard. Cancel and release are idempotent. Retry a lost acknowledgement without republishing.
- Start with 1 MiB control messages, 32 levels of nesting, 4 MiB transfer chunks and at most two buffered chunks per direction per worker. Stream larger scene manifests as blobs. Enforce the smaller of local and negotiated limits on total expanded bytes, task count and in-flight allocations. Bound network waits independently of GPU duration. Stage under private per-peer roots. Only accept blobs listed for the assignment. Recheck hashes on reuse, pin active blobs, evict unused entries under the worker's disk quota and offer purge. Default to job-scoped caching. Persistent reuse requires worker and sender opt-in. Clean abandoned staging after expiry or restart.
- Record device IDs, timing, capability decisions and transfer totals locally. Exclude absolute paths, asset contents and credentials from worker logs. Run as an unprivileged user. Workers have no output share, script runner, arbitrary file API or remote command facility.

## DR-05 · Scheduling and recovery

**Identity.** A frozen generation binds the delivery plan and input inventory to the distributed contract versions and the chosen rendering profile per shot. Task identity adds shot, frame, exact scene and settings digests, film specification, sample interval and dependency receipts. A separate attempt ID and epoch identify the current lease. Worker name, retry count, clock and network address never change the sample sequence.

Default to one backend, compatible device class, renderer build and shader revision per shot. Record actual worker, chip, OS, driver, toolchain, precision mode and binary identity per attempt. Qualify device classes with the tests in the plan. Until two devices qualify together, pin each shot to one device and distribute independent shots. Existing [cross-device evidence](../docs/PARITY_TRANSPORT.md#cross-device-4k-differences) shows rare large pixel differences even between Apple GPUs. Never interleave Metal and OptiX within a production shot in v1. A different profile requires a new generation.

**Queue.** Persist job state and a bounded ready queue. Use one in-flight frame per GPU initially. Admit a task only when the device, profile, memory, cache and transfer budgets agree. Prefer cached inputs and earliest estimated finish using observed rates. Keep faster devices fed with single-frame assignments. The coordinator evaluates only a bounded number ahead. Do not perform GPU, network or file work on the UI thread or while holding the queue actor. No local tracing unless approved.

| Event | Required transition |
| --- | --- |
| Submit | Validate before transfer, reserve generation, journal the request and return the same job for a repeated client submission ID with identical inputs. Reject conflicting reuse. |
| Work | Ready → leased → receiving → verified → committed. Committed means the output and matching receipt are durable. Progress counts each task once. |
| Pause or drain | Pause stops new assignments and lets active work commit. Drain applies to one worker. Resume rechecks identity, grants, capacity and receipts. |
| Lost worker | Initially poll every 5 seconds and expire after 30 seconds without successful renewal using the coordinator's monotonic clock. Expire the attempt before reassignment. Workers stop on missed renewals. |
| Failure | Retry transient errors up to three attempts total per task on eligible devices. Exclude a device after an invalid result or memory refusal for this task. Wait visibly if no compatible device remains. Invalid inputs fail without retry. Exhaustion requires explicit review and resume. |
| Cancel or revoke | Serialize the decision against commit. Invalidate affected attempts before requesting stop. Ignore late results. Cancel retains verified partials for explicit resume. Revocation removes the peer from eligibility. |
| Coordinator restart | Acquire the existing generation lock, advance the epoch, discard stale staging, revalidate each output and receipt, and requeue only missing or damaged partial tasks on resume. |
| Finish | Verify required outputs and movies, seal and atomically publish one generation. An integrity error on a published generation is reported without modifying it. |

The coordinator alone commits outputs through [DeliveryRunner](../Sources/PolyJobs/DeliveryRunner.swift). Verify attempt ownership, hashes, dimensions, film semantics and profile before local finishing. Recheck cancellation and lease ownership at commit. Use the existing temporary file, sync, publish and receipt order. A crash between image and receipt leaves unverified work. Retrying computation is acceptable. Publishing a second accepted result for the same task is forbidden. Never grant a remote worker access to the generation lock or final paths.

## DR-06 · Native, MCP and scripting contract

Expose one shared coordinator service in PolyJobs. An interactive host owns the queue. MCP, scripting and headless clients attach to the authorized local host through user-scoped IPC, or start an explicitly requested persistent headless host. A short-lived CLI must never strand accepted work. A missing host returns an actionable error. Clients see only jobs and devices in their granted scope.

Proposed calls below use `scene.tools` in Python. All rows remain open until exercised through all three surfaces. Keep the existing `deliver_shots` create and local run behavior intact.

| Native action | MCP tool and action | Python call |
| --- | --- | --- |
| Render Network → Devices | `render_workers` · `list` | `scene.tools.render_workers(action="list")` |
| Pair or revoke | `render_workers` · `pair`, `revoke` | `scene.tools.render_workers(action="pair", address=host)` or `scene.tools.render_workers(action="revoke", worker_id=w)` |
| This worker → Enable, limits, drain, disable or purge | `render_workers` · `configure`, `drain`, `purge` | `scene.tools.render_workers(action="configure", enabled=True, idle_only=True, memory_mib=4096, cache_mib=2048)` or `scene.tools.render_workers(action=op, worker_id=w)` for drain or purge |
| Shot delivery → Check job | `render_dispatch` · `check` | `scene.tools.render_dispatch(action="check", path=p, mode="pool", worker_ids=ids, backend="metal", include_local=False)` |
| Queue Job | `render_dispatch` · `submit` | `scene.tools.render_dispatch(action="submit", review_id=r, submission_id=s)` |
| Queue → Jobs, progress and results | `render_jobs` · `list`, `status` | `scene.tools.render_jobs(action="list")` or `scene.tools.render_jobs(action="status", job_id=j)` |
| Pause, resume or cancel | `render_jobs` · `pause`, `resume`, `cancel` | `scene.tools.render_jobs(action=op, job_id=j)` |

- Require explicit `single` or `pool` mode, a nonempty allowlist and `metal`, `cudaOptix` or `mixed` for remote checks. Mixed requires a pool with independent shots assigned to both backends. Review the worker and backend per shot and keep them fixed across retries. Single requires one remote ID and excludes local tracing. Resolve IDs against paired identities. Reject contradictory fields. Each check returns a review ID, frozen digest, eligible and excluded devices with reasons, requested grants, costs and blockers. Submission revalidates these against the reviewed inputs. A review ID is never a permission.
- Report job ID, generation, state, progress counts, per-task attempt and device, timings, verified artifacts accessible under folder grants and retry advice. Stable errors include `NOT_PAIRED`, `REVIEW_CHANGED`, `UNSUPPORTED_FEATURE`, `NO_CAPACITY`, `STALE_ATTEMPT`, `INVALID_FILM` and `SOURCE_CHANGED`. Preserve client permission and person-in-control errors.
- Trust and local service administration require the owner on that machine. Automation can initiate the same review and observe its result. It cannot confirm its own grant. Preserve MCP review and file boundaries and [script permissions](../docs/SCRIPTING.md). Require tools.run, folder access where relevant and explicit network authorization. Deny network operations from confined scripts. Deny administration, job mutations and transfer in preview, uncommitted edit transactions or noninteractive sessions without the appropriate prior grants. A script can submit a previously frozen job in a clean authorized session. Submission is an external side effect. Undo affects document edits only. A failed review leaves no job or transmitted content.
- Persist pairing and local limits per machine, queue records per user and receipts per generation. Never persist trust in a project. Bind resumption to the original authorized scope and request fresh approval for expired grants. If a paired peer is revoked, cached content on an offline machine cannot be guaranteed erased.

## DR-07 · CUDA and OptiX

Build a standalone C++ worker, Linux x86-64 first. Use CUDA for device memory, texture handling, shading support and film accumulation. Use [OptiX](https://developer.nvidia.com/rtx/ray-tracing/optix) for acceleration structures, ray traversal and programmable hit and miss behavior. Build geometry acceleration structures by mesh digest and instance structures from transforms. Keep the shader binding table, device pointers, acceleration caches and compiled GPU programs private to that adapter. A worker loads only its installed kernels.

Probe usable memory, compute capability, driver, CUDA runtime, OptiX support and a small real launch at startup. Advertise only profiles that pass. Pin and record a tested [SDK, driver and compiler combination](https://developer.nvidia.com/designworks/optix/download) per worker build. The Mac application has no NVIDIA build or runtime dependency. Keep Windows packaging behind a separate hardware gate.

Define sampling from stable pixel coordinates, sample index, dimension and seed. Match camera rays, texture filtering, light units, material equations, normal orientation, ray offsets, path termination, clamping and alpha with the reference vectors. Compare raw films before any display transform. An OptiX denoiser or backend-specific approximation requires its own explicit profile and evidence. A successful M1 run proves protocol interoperability only for the exercised implementations. CUDA support requires a real NVIDIA render, failure recovery and matched image tests.

## DR-08 · Later work

After whole-frame qualification, trial tiles with the original film coordinates and filter borders. Trial disjoint sample intervals separately using [PathTraceParts](../Sources/PolyMetal/PathTraceParts.swift) as an arithmetic reference. Verify complete coverage, discard duplicate attempts and reduce linear contributions in fixed order weighted by actual sample counts. Denoise and tone map once. Define per-pass reduction rules before enabling extra planes. Require a visible end-to-end benefit, seamless results and restart equivalence before exposing either mode. Cloud workers would require separate consent, storage retention and cost controls.
